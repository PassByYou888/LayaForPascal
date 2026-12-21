program _292_Laya_Violin_LCL;

{$mode objfpc}{$H+}

// Three suppliers, one hundred and twenty O rings each, same nominal diameter.
// The violin shows what the mean card cannot: two moulding machines mixed on
// supplier A, and a small tail above the upper limit on supplier C.

uses
  Interfaces, Forms,
  _292_Laya_Violin_LCL_Frm;

begin
  Application.Title := 'Laya Violin (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaViolinForm, LayaViolinForm);
  Application.Run;
end.
