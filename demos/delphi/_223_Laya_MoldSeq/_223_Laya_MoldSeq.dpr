program _223_Laya_MoldSeq;
// ============================================================================
//  _223_Laya_MoldSeq - 注塑换模排序 · 拖着排产、看着模温爬
//
//  Eight moulds, three mould temperatures, one machine. Drag a row and the
//  staircase chart redraws: every ramp up or down is changeover time you have
//  to eat. Adjacent-swap hill climbing shows the best order in reach.
//
//  Command line: -selftest  search, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_MoldSeq_Frm in 'Laya_MoldSeq_Frm.pas' {LayaMoldForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaMoldForm, LayaMoldForm);
  Application.Run;
end.
