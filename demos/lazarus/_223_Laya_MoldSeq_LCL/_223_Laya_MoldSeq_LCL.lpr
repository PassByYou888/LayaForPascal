program _223_Laya_MoldSeq_LCL;
// ============================================================================
//  Injection-moulding changeover sequencing - Lazarus/LCL port. Eight moulds
//  share one machine; the schedule is a drag-able list and the temperature
//  staircase shows every ramp as a slanted segment.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _223_Laya_MoldSeq_LCL_Frm;

begin
  Application.Title := 'Injection moulding changeover sequencing (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaMoldForm, LayaMoldForm);
  Application.Run;
end.
