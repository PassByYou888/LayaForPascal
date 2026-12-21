program _212_Laya_UTScan_LCL;
// ============================================================================
//  Ultrasonic inspection - Lazarus/LCL port of _212_Laya_UTScan. Plate section,
//  A-scan against the DAC line and a B-scan that fills in as the probe sweeps;
//  drag the mouse to move the probe or press 自动扫查 for the whole 380 mm.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _212_Laya_UTScan_LCL_Frm;

begin
  Application.Title := '超声检测 · 拖探头看波形（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaUTForm, LayaUTForm);
  Application.Run;
end.