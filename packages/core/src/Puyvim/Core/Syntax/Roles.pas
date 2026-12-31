unit Puyvim.Core.Syntax.Roles;

interface

type
  // What a character on the screen stands for. A color scheme has a color for each. The first ones come from the languages
  TRole = (
    Plain,
    Comment,
    Keyword,
    Text_,
    Number,
    Type_,
    Function_,
    Constant,
    Operator_,
    Preprocessor,
    Tag,
    Title,
    Emphasis,
    Added,
    Removed,
    Changed,
    Mistake,
    Todo,
    NonText,
    LineNumber,
    CurrentLineNumber,
    StatusLine,
    StatusLineOther,
    Separator,
    TabLine,
    TabLineCurrent,
    MessageInfo,
    MessageWarning,
    MessageError,
    Prompt,
    Menu,
    MenuCurrent,
    ModeText
  );

// The names in the files, such as `current_line_number`
function RoleName(Role: TRole): string;
function TryRoleOfName(const Name: string; out Role: TRole): Boolean;

implementation

const
  Names: array[TRole] of string = (
    'plain',
    'comment',
    'keyword',
    'string',
    'number',
    'type',
    'function',
    'constant',
    'operator',
    'preprocessor',
    'tag',
    'title',
    'emphasis',
    'added',
    'removed',
    'changed',
    'error',
    'todo',
    'non_text',
    'line_number',
    'current_line_number',
    'status_line',
    'other_status_line',
    'separator',
    'tab_line',
    'current_tab',
    'message',
    'warning',
    'error_message',
    'prompt',
    'menu',
    'current_menu_item',
    'mode'
  );

function RoleName(Role: TRole): string;
begin
  Result := Names[Role];
end;

function TryRoleOfName(const Name: string; out Role: TRole): Boolean;
begin
  Role := TRole.Plain;
  for var Each := Low(TRole) to High(TRole) do
    if Names[Each] = Name then
    begin
      Role := Each;
      Exit(True);
    end;
  Result := False;
end;

end.
