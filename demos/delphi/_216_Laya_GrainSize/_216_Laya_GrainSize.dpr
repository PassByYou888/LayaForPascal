program _216_Laya_GrainSize;
// ============================================================================
//  _216_Laya_GrainSize - 金相晶粒度 · 这块料是几级
//
//  Heat treatment sign-off needs a grain size number (GB/T 6394 intercept
//  method). Counting boundaries by eye three times gives three numbers; the
//  report still carries one G. Here the micrograph is generated for real and
//  the operator draws a test line: crossings, mean intercept, grade, verdict.
//
//  Command line: -selftest  auto-measure three lines, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_GrainSize_Frm in 'Laya_GrainSize_Frm.pas' {LayaGrainForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaGrainForm, LayaGrainForm);
  Application.Run;
end.