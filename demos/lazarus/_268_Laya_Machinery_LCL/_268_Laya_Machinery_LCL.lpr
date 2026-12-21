program _268_Laya_Machinery_LCL;

{$mode objfpc}{$H+}

// Parallel coordinates over eight criteria for eight compressor quotes: the
// cheapest machine is not the cheapest over five years of electricity.

uses
  Interfaces, Forms,
  _268_Laya_Machinery_LCL_Frm;

begin
  Application.Title := 'Laya Machinery (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaMachineryForm, LayaMachineryForm);
  Application.Run;
end.
