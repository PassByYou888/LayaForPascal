program _256_Laya_RiceBowl_LCL;

{$mode objfpc}{$H+}

// A 28 CNY rice bowl in a 40 sqm Chengdu shop: waterfall from listed price down to
// net profit, plus net profit against delivery share and the 3 CNY survival line.

uses
  Interfaces, Forms,
  _256_Laya_RiceBowl_LCL_Frm;

begin
  Application.Title := 'Laya RiceBowl (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaRiceBowlForm, LayaRiceBowlForm);
  Application.Run;
end.
