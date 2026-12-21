program _208_Laya_CutNest_LCL;
// ============================================================================
//  Cutting room nesting - Lazarus/LCL port of _208_Laya_CutNest. Two marker
//  layouts on one 150 cm roll, width-first against length-first, priced at
//  real cloth and spread costs. Click a card to price it; ask laya to pick one.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _208_Laya_CutNest_LCL_Frm;

begin
  Application.Title := '裁床套裁（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaCutForm, LayaCutForm);
  Application.Run;
end.