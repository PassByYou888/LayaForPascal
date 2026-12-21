program _214_Laya_InjMold_LCL;
// ============================================================================
//  Injection moulding tuning - Lazarus/LCL port of _214_Laya_InjMold. The same
//  reject-rate surface, the same two optimisers (Z.Learn.NLOPT Nelder-Mead and
//  BOBYQA); every evaluation is drawn as one trial shot.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _214_Laya_InjMold_LCL_Frm;

begin
  Application.Title := '注塑调机 · 试模点落在哪（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaInjForm, LayaInjForm);
  Application.Run;
end.