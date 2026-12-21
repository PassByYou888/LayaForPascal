program _231_Laya_LeakLocate_LCL;
// ============================================================================
//  Leak location on a water main from two pressure sensors - Lazarus/LCL port.
//  Drag the B trace until the two leak bursts line up, then compare your offset
//  with the lag the normalised cross correlation finds.
//
//  Command line: -selftest   align on the correlation peak, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _231_Laya_LeakLocate_LCL_Frm;

begin
  Application.Title := 'Leak location from two pressure sensors (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaLeakForm, LayaLeakForm);
  Application.Run;
end.
