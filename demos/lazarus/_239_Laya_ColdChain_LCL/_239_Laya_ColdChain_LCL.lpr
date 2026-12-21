program _239_Laya_ColdChain_LCL;
// ============================================================================
//  Broken cold chain: mean kinetic temperature and shelf-life consumption of a
//  192 h logger trace, swept across 17 failure severities, with the release /
//  hold / reject decision at 7.5 C and 8.0 C.
//
//  Command line: -selftest             log three severities, snapshot, exit
//                -selftest -attach      same, but ask a live laya service first
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _239_Laya_ColdChain_LCL_Frm;

begin
  Application.Title := 'Cold chain release decision (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaColdForm, LayaColdForm);
  Application.Run;
end.
