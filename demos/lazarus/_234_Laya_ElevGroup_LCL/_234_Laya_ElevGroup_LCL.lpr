program _234_Laya_ElevGroup_LCL;
// ============================================================================
//  Office tower lift group control: three dispatch rules over one hour of
//  morning up-peak traffic - LCL.
//
//  Command line: -selftest   run all three rules, snapshot with "nearest", exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _234_Laya_ElevGroup_LCL_Frm;

begin
  Application.Title := 'Lift group control (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaElevForm, LayaElevForm);
  Application.Run;
end.