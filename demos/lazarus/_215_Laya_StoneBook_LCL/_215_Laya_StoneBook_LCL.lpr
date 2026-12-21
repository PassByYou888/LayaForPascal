program _215_Laya_StoneBook_LCL;
// ============================================================================
//  Book-matched slab alignment - Lazarus/LCL port of _215_Laya_StoneBook. Both
//  halves are rendered from the same procedural stone field, so dragging the
//  right slab really breaks the grain at the seam and the loupe shows it.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _215_Laya_StoneBook_LCL_Frm;

begin
  Application.Title := '岩板对花 · 缝对不上差几毫米（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaStoneForm, LayaStoneForm);
  Application.Run;
end.
