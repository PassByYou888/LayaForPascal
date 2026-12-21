program _222_Laya_RotorBalance_LCL;
// ============================================================================
//  Rotor balancing - Lazarus/LCL port of _222_Laya_RotorBalance. A polar
//  correction disc where weights are dropped and dragged; the residual vector,
//  eccentricity, vibration and ISO 1940 grade all update live.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _222_Laya_RotorBalance_LCL_Frm;

begin
  Application.Title := 'Rotor balancing - weights on a polar disc (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaRotorForm, LayaRotorForm);
  Application.Run;
end.
