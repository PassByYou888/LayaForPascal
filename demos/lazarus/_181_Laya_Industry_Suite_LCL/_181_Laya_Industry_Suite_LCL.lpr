program _181_Laya_Industry_Suite_LCL;
// ============================================================================
//  Lazarus / LCL front end for the multi-industry decision desk.
//
//  The form and every widget come from _181_Laya_Industry_Suite_LCL_Frm.lfm -
//  no control is created in code. See the unit header for what the demo does
//  and which runtime files it owns.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _181_Laya_Industry_Suite_LCL_Frm;

begin
  Application.Title := '多行业判定台 · laya 结构化判定';
  Application.Initialize;
  Application.CreateForm(TLayaIndustrySuiteForm, LayaIndustrySuiteForm);
  Application.Run;
end.
