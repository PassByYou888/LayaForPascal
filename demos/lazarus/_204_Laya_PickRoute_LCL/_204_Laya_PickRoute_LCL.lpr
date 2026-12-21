program _204_Laya_PickRoute_LCL;
// ============================================================================
//  Warehouse pick route - Lazarus/LCL port of _204_Laya_PickRoute.
//  One pick list, three walking strategies on one floor plan, one cart that
//  actually runs the route. laya drafts a strategy; the ruler decides.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _204_Laya_PickRoute_LCL_Frm;

begin
  Application.Title := '仓库拣货路线（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaPickForm, LayaPickForm);
  Application.Run;
end.