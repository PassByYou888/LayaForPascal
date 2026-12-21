program _217_Laya_RelayCoord_LCL;
// ============================================================================
//  Relay coordination - Lazarus/LCL port of _217_Laya_RelayCoord. Three IEC
//  60255 inverse curves on log-log axes, the fault current is dragged with the
//  mouse and the discrimination margin is computed over the whole 1.2-12 kA
//  sweep.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _217_Laya_RelayCoord_LCL_Frm;

begin
  Application.Title := '继电保护定值 · 越级跳闸从哪来（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaRelayForm, LayaRelayForm);
  Application.Run;
end.
