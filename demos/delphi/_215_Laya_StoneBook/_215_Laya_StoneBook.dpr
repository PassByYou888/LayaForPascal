program _215_Laya_StoneBook;
// ============================================================================
//  _215_Laya_StoneBook - 岩板对花 · 缝对不上差几毫米
//
//  Book matched slabs must meet at the seam. "Slightly off" is either 2 mm
//  (trim it) or 8 mm (pick another slab) and nobody measures it by eye.
//  Both halves are rendered from one coherent marble field, so a real seam
//  difference can be measured: dx/dy, grey difference, grain lag, fit percent.
//
//  Command line: -selftest  start from a planted offset, auto-align, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_StoneBook_Frm in 'Laya_StoneBook_Frm.pas' {LayaStoneForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaStoneForm, LayaStoneForm);
  Application.Run;
end.
