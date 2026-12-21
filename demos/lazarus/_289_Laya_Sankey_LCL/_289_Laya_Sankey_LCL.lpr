program _289_Laya_Sankey_LCL;

{$mode objfpc}{$H+}

// Six hundred and twenty thousand kWh a month, but only seventy three percent
// reaches the product. A sankey diagram turns the meter reading into three piles
// so the leak survey, and not the lamp order, gets the budget first.

uses
  Interfaces, Forms,
  _289_Laya_Sankey_LCL_Frm;

begin
  Application.Title := 'Laya Sankey (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaSankeyForm, LayaSankeyForm);
  Application.Run;
end.
