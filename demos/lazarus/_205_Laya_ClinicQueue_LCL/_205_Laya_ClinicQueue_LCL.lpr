program _205_Laya_ClinicQueue_LCL;
// ============================================================================
//  Outpatient queue sandbox - Lazarus/LCL port of _205_Laya_ClinicQueue.
//  One walk-in day replayed with 4, 5 or 6 doctors; a doctor-day Gantt and a
//  waiting histogram next to it. laya drafts the roster; the 85% target rules.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _205_Laya_ClinicQueue_LCL_Frm;

begin
  Application.Title := '门诊候诊沙盘（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaClinicForm, LayaClinicForm);
  Application.Run;
end.