unit Puyvim.Web.App;

// puyvim in a web page.

interface

function RunPuyvimWeb: Integer;

implementation

uses
  Puy.Browser,
  Puy.Runtime,
  Puy.Tasks,
  Puyvim.Core.Engine.Areas,
  Puyvim.Core.Engine.Editor,
  Puyvim.Core.Engine.Host,
  Puyvim.Web.Page,
  Puyvim.Web.WebHost,
  System.Math,
  System.SysUtils;

const
  FirstFile = 'welcome.md';

// False when the page is gone
function RunOnce(const Host: IHost; const Page: TPage): Boolean;
begin
  var Frontend := TWebFrontend.Create(Host, Page);
  var Editor := TEditor.Create(Host, Frontend);
  try
    Frontend.Editor := Editor;
    Editor.Commands.VersionText := 'puyvim ' + TRuntime.BuildInfo.PackageVersion;
    Editor.Session.Registers.Clipboard := TWebClipboard.Create(
      Page,
      procedure(Text: string)
      begin
        Frontend.Send(Text);
      end
    );
    Page.OnCopy := function: string
    begin
      // What is selected, or the line of the cursor
      var Session := Editor.Session;
      var Area := AreaOfLines(Session.Window.Cursor.Line, Session.Window.Cursor.Line);
      if Session.Visual.IsActive then
        Area := AreaOfVisual(Session);
      Result := TextOf(Session, Area).AsText;
    end;
    Editor.LoadSettings('');
    Editor.Session.ScreenWidth := Max(10, Page.Size.Columns);
    Editor.Session.ScreenHeight := Max(4, Page.Size.Rows);
    Editor.Session.Arrange;
    Frontend.Run(
      procedure
      begin
        var Opening := Default(TOpening);
        Opening.Paths := [FirstFile];
        Editor.Open(Opening);
      end
    );
    Editor.Finish;
  finally
    Page.OnCopy := nil;
    Frontend.Editor := nil;
    Editor.Free;
  end;
  Frontend.Send(
    #27'[2J'#27'[Hpuyvim has ended. Your files are still here.'#13#10#13#10'Press a key to start it again. '
  );
  Result := Frontend.WaitForKey;
end;

function RunPuyvimWeb: Integer;
begin
  Result := 0;
  var Page := TPage.Create;
  // Answers the calls of the page
  TTask.Detached(
    procedure
    begin
      TBrowser.Run;
    end
  );
  var Host: IHost := TWebHost.Create;
  try
    while RunOnce(Host, Page) do
    begin
      // The files stay for the next time
    end;
  except
    on E: Exception do
    begin
      WriteLn(ErrOutput, 'puyvim: ', E.ClassName, ': ', E.Message);
      Result := 1;
    end;
  end;
end;

end.
