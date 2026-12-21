program _190_Laya_SpcCapability_LCL;
// ============================================================================
//  Xbar-R control chart and process capability - Lazarus/LCL port of _190 VCL.
//  Limits from the first 20 subgroups, Western Electric rules over all 30,
//  Cp/Cpk on the within sigma and Pp/Ppk on the overall sigma.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _190_Laya_SpcCapability_LCL_Frm;

begin
  Application.Title := '过程能力 · Xbar-R 与 Cp/Cpk';
  Application.Initialize;
  Application.CreateForm(TLayaSpcForm, LayaSpcForm);
  Application.Run;
end.
