program _180_Laya_Gov_Dispatch_LCL;
// ============================================================================
//  Lazarus / LCL front end for the 12345 dispatch desk.
//
//  The form and every widget come from _180_Laya_Gov_Dispatch_LCL_Frm.lfm - no
//  control is created in code. See the unit header for what the demo does and
//  which runtime files it owns.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _180_Laya_Gov_Dispatch_LCL_Frm;

begin
  Application.Title := '12345 政务热线 · laya 智能派单';
  Application.Initialize;
  Application.CreateForm(TLayaGovDispatchForm, LayaGovDispatchForm);
  Application.Run;
end.
