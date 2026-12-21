program _248_Laya_Rigging_LCL;

{$mode objfpc}{$H+}

// Two-leg lift demo: statics of one hook and two slings, sling angle trade-off.
// Build with lazbuild against _248_Laya_Rigging_LCL.lpi; the exe lands in ..\Binary.

uses
  Interfaces, Forms,
  _248_Laya_Rigging_LCL_Frm;

begin
  Application.Title := 'Laya Rigging (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaRiggingForm, LayaRiggingForm);
  Application.Run;
end.
