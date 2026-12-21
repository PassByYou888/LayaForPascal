program _181_Laya_Industry_Suite;
// ============================================================================
//  _181_Laya_Industry_Suite - 12345 hotline dispatch with the laya decision engine.
//
//  What the demo shows: a free-text citizen request becomes a structured
//  dispatch card (owning department + probability, urgency level, caller
//  emotion) plus a gate decision (auto dispatch / suggest / human review).
//  The batch run shows why this is worth doing: six tickets, one call, and a
//  measurable auto-dispatch rate.
//
//  Everything the exe needs lives next to it:
//      _181_Laya_Industry_Suite_service.json   python + library root (editable)
//      _181_Laya_Industry_Suite_cases.txt      the sample tickets (written on start)
//      _181_Laya_Industry_Suite_run.log        what happened
//      _181_Laya_Industry_Suite_output.csv     the batch result
//      _181_Laya_Industry_Suite_screen.png     screenshot on close
//      _181_Laya_Industry_Suite_boot.log       start-up trace, kept only on failure
//
//  Command line:
//      -selftest        run everything, screenshot, close
//
//  The boot log exists because a form that fails to load its .dfm dies before
//  FormCreate can open the run log, and a GUI process that vanishes with no
//  trace is very hard to diagnose on a machine we cannot debug interactively.
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Winapi.Windows, System.SysUtils, System.Classes, Vcl.Forms, Vcl.Dialogs,
  Laya_Industry_Suite_Frm in 'Laya_Industry_Suite_Frm.pas' {LayaIndustrySuiteForm};

var
  GBootLog: string;
  GBootLines: TStringList;

procedure Boot(const S: string);
begin
  if GBootLines = nil then
    Exit;
  GBootLines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + S);
  GBootLines.SaveToFile(GBootLog, TEncoding.UTF8);
end;

begin
  GBootLog := ChangeFileExt(ParamStr(0), '') + '_boot.log';
  DeleteFile(GBootLog);
  GBootLines := TStringList.Create;
  Boot('boot: start');
  try
    Application.Initialize;
    Application.MainFormOnTaskbar := True;
    Boot('boot: application initialised');
    Application.CreateForm(TLayaIndustrySuiteForm, LayaIndustrySuiteForm);
    Boot('boot: main form created');
    Application.Run;
    Boot('boot: run returned');
  except
    on E: Exception do
      begin
        Boot('boot: EXCEPTION ' + E.ClassName + ': ' + E.Message);
        MessageBox(0, PChar(E.ClassName + ': ' + E.Message), 'start-up failed', MB_ICONERROR);
      end;
  end;
  GBootLines.Free;
end.
