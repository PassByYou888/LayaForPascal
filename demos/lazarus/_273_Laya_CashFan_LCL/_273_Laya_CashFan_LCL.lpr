program _273_Laya_CashFan_LCL;

{$mode objfpc}{$H+}

// Five hundred Monte Carlo cash paths over forty selling days: a fan chart shows
// how far the balance can fall, so stocking for the peak does not drain the till.

uses
  Interfaces, Forms,
  _273_Laya_CashFan_LCL_Frm;

begin
  Application.Title := 'Laya CashFan (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaCashFanForm, LayaCashFanForm);
  Application.Run;
end.
