program _201_Laya_StatConsole_LCL;
// ============================================================================
//  Statistics console - Lazarus/LCL port of _201_Laya_StatConsole.
//  A console window: local maths (desc / corr / reg / hist) plus one natural
//  language sentence routed by laya into a command.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _201_Laya_StatConsole_LCL_Frm;

begin
  Application.Title := '统计台（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaStatForm, LayaStatForm);
  Application.Run;
end.