program _179_Laya_Health_LCL;
// ============================================================================
//  Lazarus / LCL front end for the laya service.
//
//  The form and every widget come from Laya_Health_LCL_Frm.lfm - no control is
//  created in code. See the unit header for what the demo does.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  Laya_Health_LCL_Frm;

begin
  Application.Title := 'Laya service console';
  Application.Initialize;
  Application.CreateForm(TLayaHealthForm, LayaHealthForm);
  Application.Run;
end.
