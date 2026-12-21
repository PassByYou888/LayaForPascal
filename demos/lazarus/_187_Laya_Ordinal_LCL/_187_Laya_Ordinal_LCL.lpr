program _187_Laya_Ordinal_LCL;
// ============================================================================
//  LayA ordinal grading - Lazarus/LCL port of the VCL demo _187.
//  One score question gives a distribution over three legend levels plus the
//  expectation; the window measures what those three views agree about.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _187_Laya_Ordinal_LCL_Frm;

begin
  Application.Title := '序数分级 · laya 的 score 答案怎么读';
  Application.Initialize;
  Application.CreateForm(TLayaOrdForm, LayaOrdForm);
  Application.Run;
end.
