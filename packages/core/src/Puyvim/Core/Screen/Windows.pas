unit Puyvim.Core.Screen.Windows;

// Windows, how a tab page is split into them, and the tab pages.

interface

uses
  Puyvim.Core.Config.Options,
  Puyvim.Core.Text.Documents,
  Puyvim.Core.Text.Positions,
  System.Generics.Collections;

const
  // The wanted cell after `$`
  EndOfLine = MaxInt;

type
  TJump = record
    Document: TDocument;
    Pos: TPos;
  end;

  TWindow = class
  private
    FOptions: TOptions;
    FListened: TDictionary<TDocument, Integer>;
    procedure Listen;
  public
    Document: TDocument;
    Cursor: TPos;
    // The cell that `j` and `k` try to keep
    Want: Integer;
    // The first line and the first cell to show
    Top: Integer;
    Left: Integer;
    // The rows of the first line that are left out, when it has more than the window
    Skip: Integer;
    // Ctrl-F may leave the last lines at the top, whatever 'scrolloff' says, until the cursor moves
    PinnedTop: Integer;
    PinnedLine: Integer;
    // Where the text is on the screen
    X: Integer;
    Y: Integer;
    Width: Integer;
    // Without the status line
    Height: Integer;
    HasStatus: Boolean;
    Jumps: TList<TJump>;
    // Where Ctrl-O is in the list; its count when no jump was taken back
    JumpIndex: Integer;
    ChangeIndex: Integer;
    // The buffer before this one, for `#`
    Alternate: TDocument;
    PreviousJump: TPos;
    constructor Create(const ADocument: TDocument; const AOptions: TOptions);
    destructor Destroy; override;
    procedure Show(const ADocument: TDocument);
    procedure AddJump;
    // Drops the buffer from the lists
    procedure Forget(const ADocument: TDocument);
    property Options: TOptions read FOptions;
  end;

  TSplit = class(TRefObject)
  public
    // Of a leaf
    Window: TWindow;
    // Side by side, or one above the other
    IsRow: Boolean;
    Children: TArray<TSplit>;
    // The share of its parent, in cells with the status line or the separator
    Size: Integer;
    constructor Create(const AWindow: TWindow);
    function CountAlong(Row: Boolean): Integer;
  end;

  TTabPage = class
  private
    FRoot: TSplit;
    FCurrent: TWindow;
    FPrevious: TWindow;
    FX: Integer;
    FY: Integer;
    FWidth: Integer;
    FHeight: Integer;
    FLastStatus: Integer;
    procedure Collect(const Split: TSplit; const Into: TList<TWindow>);
    procedure Place(const Split: TSplit; X, Y, Width, Height: Integer);
    procedure Equalize(const Split: TSplit);
    function FindPath(
      const Split: TSplit;
      const Window: TWindow;
      const Path: TList<TSplit>
    ): Boolean;
    function GetWindows: TArray<TWindow>;
    procedure SetCurrent(const Window: TWindow);
  public
    constructor Create(const Window: TWindow);
    destructor Destroy; override;
    // LastStatus is the option 'laststatus'
    procedure Arrange(X, Y, Width, Height, LastStatus: Integer);
    procedure SplitWindow(const New: TWindow; Vertical, After: Boolean; Size: Integer);
    // The window is freed. Not for the last one
    procedure Close(const Window: TWindow);
    procedure MakeEqual;
    // Rows or columns more for the window
    procedure Resize(const Window: TWindow; Vertical: Boolean; Size: Integer);
    // The window next to the current one: `h`, `j`, `k` or `l`
    function Neighbour(Direction: Char): TWindow;
    // `Ctrl-W H` and the like
    procedure MoveToEdge(Direction: Char);
    procedure Exchange(const A, B: TWindow);
    property Windows: TArray<TWindow> read GetWindows;
    property Current: TWindow read FCurrent write SetCurrent;
    property Previous: TWindow read FPrevious;
  end;

implementation

uses
  System.Math,
  System.SysUtils;

{ TWindow }

constructor TWindow.Create(const ADocument: TDocument; const AOptions: TOptions);
begin
  inherited Create;
  FOptions := TOptions.Create;
  FOptions.CopyFrom(AOptions);
  FListened := TDictionary<TDocument, Integer>.Create;
  Jumps := TList<TJump>.Create;
  Height := 1;
  Width := 80;
  Show(ADocument);
end;

destructor TWindow.Destroy;
begin
  for var Pair in FListened do
    Pair.Key.Unlisten(Pair.Value);
  FListened.Free;
  Jumps.Free;
  inherited;
end;

procedure TWindow.Show(const ADocument: TDocument);
begin
  if (Document <> nil) and (Document <> ADocument) then
  begin
    Document.Cursor := Cursor;
    Document.LastExit := Cursor;
    Alternate := Document;
  end;
  Document := ADocument;
  Cursor := TPos.At(
    EnsureRange(ADocument.Cursor.Line, 1, ADocument.LineCount),
    ADocument.Cursor.Col
  );
  Want := 0;
  Top := Max(1, Cursor.Line - Height div 2);
  Left := 0;
  ChangeIndex := MaxInt;
  Listen;
end;

procedure TWindow.Listen;
begin
  if FListened.ContainsKey(Document) then
    Exit;
  var Source := Document;
  var Id := Document.Listen(
    procedure(First, OldCount, NewCount: Integer)
    begin
      if OldCount = NewCount then
        Exit;
      for var I := 0 to Jumps.Count - 1 do
        if Jumps[I].Document = Source then
        begin
          var Jump := Jumps[I];
          if Jump.Pos.Line >= First + OldCount then
            Inc(Jump.Pos.Line, NewCount - OldCount)
          else if Jump.Pos.Line >= First + NewCount then
            Jump.Pos.Line := Max(1, First);
          Jumps[I] := Jump;
        end;
      if Document <> Source then
        Exit;
      if PreviousJump.Line >= First + OldCount then
        Inc(PreviousJump.Line, NewCount - OldCount)
      else if PreviousJump.Line >= First + NewCount then
        PreviousJump := Default(TPos);
      if Top >= First + OldCount then
        Inc(Top, NewCount - OldCount)
      else if Top > First + NewCount then
        Top := First + NewCount;
      Top := EnsureRange(Top, 1, Source.LineCount);
    end
  );
  FListened.Add(Document, Id);
end;

procedure TWindow.AddJump;
begin
  PreviousJump := Cursor;
  // One entry for each line, the newest
  for var I := Jumps.Count - 1 downto 0 do
    if (Jumps[I].Document = Document) and (Jumps[I].Pos.Line = Cursor.Line) then
      Jumps.Delete(I);
  var Jump := Default(TJump);
  Jump.Document := Document;
  Jump.Pos := Cursor;
  Jumps.Add(Jump);
  if Jumps.Count > 100 then
    Jumps.Delete(0);
  JumpIndex := Jumps.Count;
end;

procedure TWindow.Forget(const ADocument: TDocument);
begin
  for var I := Jumps.Count - 1 downto 0 do
    if Jumps[I].Document = ADocument then
      Jumps.Delete(I);
  JumpIndex := Min(JumpIndex, Jumps.Count);
  var Id := 0;
  if FListened.TryGetValue(ADocument, Id) then
  begin
    ADocument.Unlisten(Id);
    FListened.Remove(ADocument);
  end;
  if Alternate = ADocument then
    Alternate := nil;
end;

{ TSplit }

constructor TSplit.Create(const AWindow: TWindow);
begin
  inherited Create;
  Window := AWindow;
end;

function TSplit.CountAlong(Row: Boolean): Integer;
begin
  if Window <> nil then
    Exit(1);
  Result := 0;
  for var Child in Children do
    if IsRow = Row then
      Inc(Result, Child.CountAlong(Row))
    else
      Result := Max(Result, Child.CountAlong(Row));
end;

{ TTabPage }

constructor TTabPage.Create(const Window: TWindow);
begin
  inherited Create;
  FRoot := TSplit.Create(Window);
  FCurrent := Window;
end;

destructor TTabPage.Destroy;
begin
  for var Window in Windows do
    Window.Free;
  inherited;
end;

procedure TTabPage.Collect(const Split: TSplit; const Into: TList<TWindow>);
begin
  if Split.Window <> nil then
    Into.Add(Split.Window);
  for var Child in Split.Children do
    Collect(Child, Into);
end;

function TTabPage.GetWindows: TArray<TWindow>;
begin
  var All := TList<TWindow>.Create;
  try
    Collect(FRoot, All);
    Result := All.ToArray;
  finally
    All.Free;
  end;
end;

procedure TTabPage.SetCurrent(const Window: TWindow);
begin
  if Window = FCurrent then
    Exit;
  FPrevious := FCurrent;
  FCurrent := Window;
end;

procedure TTabPage.Place(const Split: TSplit; X, Y, Width, Height: Integer);
begin
  if Split.Window <> nil then
  begin
    var Window := Split.Window;
    Window.X := X;
    Window.Y := Y;
    // A window that is not at the right edge has a column for the separator
    Window.Width := Max(1, Width - Ord(X + Width < FX + FWidth));
    var IsLast := Y + Height >= FY + FHeight;
    Window.HasStatus := not IsLast or (FLastStatus = 2) or
        ((FLastStatus = 1) and (FRoot.Window = nil));
    Window.Height := Max(1, Height - Ord(Window.HasStatus));
    Exit;
  end;
  var Total := IfThen(Split.IsRow, Width, Height);
  var Sum := 0;
  for var Child in Split.Children do
    Inc(Sum, Child.Size);
  // The sizes follow the change of the parent in proportion
  var Rest := Total;
  for var I := 0 to High(Split.Children) do
  begin
    var Child := Split.Children[I];
    if I = High(Split.Children) then
      Child.Size := Rest
    else if (Sum <> Total) and (Sum > 0) then
      Child.Size := Max(2, Child.Size * Total div Sum);
    Dec(Rest, Child.Size);
    if Split.IsRow then
    begin
      Place(Child, X, Y, Child.Size, Height);
      Inc(X, Child.Size);
    end
    else
    begin
      Place(Child, X, Y, Width, Child.Size);
      Inc(Y, Child.Size);
    end;
  end;
end;

procedure TTabPage.Arrange(X, Y, Width, Height, LastStatus: Integer);
begin
  FX := X;
  FY := Y;
  FWidth := Width;
  FHeight := Height;
  FLastStatus := LastStatus;
  FRoot.Size := IfThen(FRoot.IsRow, Width, Height);
  Place(FRoot, X, Y, Width, Height);
end;

procedure TTabPage.Equalize(const Split: TSplit);
begin
  if Split.Window <> nil then
    Exit;
  var Counts := 0;
  for var Child in Split.Children do
    Inc(Counts, Child.CountAlong(Split.IsRow));
  for var Child in Split.Children do
  begin
    // Only the proportion matters: Place makes them fit
    Child.Size := 1000 * Child.CountAlong(Split.IsRow) div Counts;
    Equalize(Child);
  end;
end;

procedure TTabPage.MakeEqual;
begin
  Equalize(FRoot);
  Arrange(FX, FY, FWidth, FHeight, FLastStatus);
end;

function TTabPage.FindPath(
  const Split: TSplit;
  const Window: TWindow;
  const Path: TList<TSplit>
): Boolean;
begin
  Path.Add(Split);
  if Split.Window = Window then
    Exit(True);
  for var Child in Split.Children do
    if FindPath(Child, Window, Path) then
      Exit(True);
  Path.Delete(Path.Count - 1);
  Result := False;
end;

function IndexIn(const Parent, Child: TSplit): Integer;
begin
  Result := 0;
  while Parent.Children[Result] <> Child do
    Inc(Result);
end;

procedure TTabPage.SplitWindow(const New: TWindow; Vertical, After: Boolean; Size: Integer);
begin
  var Path := TList<TSplit>.Create;
  try
    FindPath(FRoot, FCurrent, Path);
    var Leaf := Path.Last;
    var Added := TSplit.Create(New);
    var Parent: TSplit := nil;
    if Path.Count > 1 then
      Parent := Path[Path.Count - 2];
    if (Parent = nil) or (Parent.IsRow <> Vertical) then
    begin
      // The leaf becomes a split with the old window in it
      var Old := TSplit.Create(Leaf.Window);
      Leaf.Window := nil;
      Leaf.IsRow := Vertical;
      Old.Size := IfThen(Vertical, FCurrent.Width + 1, FCurrent.Height + Ord(FCurrent.HasStatus));
      Leaf.Children := [Old];
      Parent := Leaf;
      Leaf := Old;
    end;
    var Index := IndexIn(Parent, Leaf);
    var Whole := Leaf.Size;
    if Size > 0 then
      Added.Size := EnsureRange(Size + 1, 2, Max(2, Whole - 2))
    else
      Added.Size := Whole div 2;
    Leaf.Size := Whole - Added.Size;
    Insert(Added, Parent.Children, Index + Ord(After));
  finally
    Path.Free;
  end;
  FPrevious := FCurrent;
  FCurrent := New;
  if Size <= 0 then
    MakeEqual
  else
    Arrange(FX, FY, FWidth, FHeight, FLastStatus);
end;

procedure TTabPage.Close(const Window: TWindow);
begin
  var Path := TList<TSplit>.Create;
  try
    FindPath(FRoot, Window, Path);
    var Leaf := Path.Last;
    var Parent := Path[Path.Count - 2];
    var Index := IndexIn(Parent, Leaf);
    Delete(Parent.Children, Index, 1);
    if Length(Parent.Children) = 1 then
    begin
      // The only child takes the place of the split
      var Only := Parent.Children[0];
      Parent.Window := Only.Window;
      Parent.IsRow := Only.IsRow;
      Parent.Children := Only.Children;
      if (Path.Count > 2) and (Parent.Window = nil) and
          (Path[Path.Count - 3].IsRow = Parent.IsRow) then
      begin
        var Above := Path[Path.Count - 3];
        var At := IndexIn(Above, Parent);
        Above.Children := Copy(Above.Children, 0, At) + Parent.Children +
            Copy(Above.Children, At + 1, Length(Above.Children));
      end;
    end;
    if FCurrent = Window then
    begin
      var All := Windows;
      if (FPrevious <> nil) and (FPrevious <> Window) then
        FCurrent := FPrevious
      else
        FCurrent := All[EnsureRange(Index - 1, 0, High(All))];
      FPrevious := nil;
    end;
    if FPrevious = Window then
      FPrevious := nil;
  finally
    Path.Free;
  end;
  Window.Free;
  MakeEqual;
end;

procedure TTabPage.Resize(const Window: TWindow; Vertical: Boolean; Size: Integer);
begin
  var Path := TList<TSplit>.Create;
  try
    FindPath(FRoot, Window, Path);
    for var I := Path.Count - 1 downto 1 do
    begin
      var Parent := Path[I - 1];
      if Parent.IsRow <> Vertical then
        Continue;
      var Index := IndexIn(Parent, Path[I]);
      var Total := 0;
      for var Child in Parent.Children do
        Inc(Total, Child.Size);
      var Change := EnsureRange(Size + 1, 2, Total - 2 * High(Parent.Children)) - Path[I].Size;
      Inc(Path[I].Size, Change);
      // The windows after it give the space, then the ones before it
      var Order: TArray<Integer> := nil;
      for var J := Index + 1 to High(Parent.Children) do
        Order := Order + [J];
      for var J := Index - 1 downto 0 do
        Order := Order + [J];
      for var J in Order do
      begin
        var Given := Min(Change, Parent.Children[J].Size - 2);
        Dec(Parent.Children[J].Size, Given);
        Dec(Change, Given);
        if Change = 0 then
          Break;
      end;
      Break;
    end;
  finally
    Path.Free;
  end;
  Arrange(FX, FY, FWidth, FHeight, FLastStatus);
end;

function TTabPage.Neighbour(Direction: Char): TWindow;
begin
  Result := nil;
  var X := FCurrent.X + Min(FCurrent.Width - 1, Max(0, FCurrent.Width div 2));
  var Y := FCurrent.Y + Min(FCurrent.Height - 1, Max(0, FCurrent.Cursor.Line - FCurrent.Top));
  case Direction of
    'h': X := FCurrent.X - 2;
    'l': X := FCurrent.X + FCurrent.Width + 1;
    'k': Y := FCurrent.Y - 2;
    'j': Y := FCurrent.Y + FCurrent.Height + 1;
  end;
  for var Window in Windows do
    if (X >= Window.X) and (X <= Window.X + Window.Width) and (Y >= Window.Y) and
        (Y <= Window.Y + Window.Height) and (Window <> FCurrent) then
      Exit(Window);
end;

procedure TTabPage.MoveToEdge(Direction: Char);
begin
  if FRoot.Window <> nil then
    Exit;
  var Moved := FCurrent;
  var Path := TList<TSplit>.Create;
  try
    FindPath(FRoot, Moved, Path);
    var Parent := Path[Path.Count - 2];
    Delete(Parent.Children, IndexIn(Parent, Path.Last), 1);
    if Length(Parent.Children) = 1 then
    begin
      var Only := Parent.Children[0];
      Parent.Window := Only.Window;
      Parent.IsRow := Only.IsRow;
      Parent.Children := Only.Children;
    end;
  finally
    Path.Free;
  end;
  var Row := (Direction = 'H') or (Direction = 'L');
  var Leaf := TSplit.Create(Moved);
  var Rest: TArray<TSplit> := [FRoot];
  if (FRoot.Window = nil) and (FRoot.IsRow = Row) then
    Rest := FRoot.Children;
  FRoot := TSplit.Create(nil);
  FRoot.IsRow := Row;
  if (Direction = 'H') or (Direction = 'K') then
    FRoot.Children := [Leaf] + Rest
  else
    FRoot.Children := Rest + [Leaf];
  MakeEqual;
end;

procedure TTabPage.Exchange(const A, B: TWindow);
begin
  var First := TList<TSplit>.Create;
  var Second := TList<TSplit>.Create;
  try
    FindPath(FRoot, A, First);
    FindPath(FRoot, B, Second);
    First.Last.Window := B;
    Second.Last.Window := A;
  finally
    First.Free;
    Second.Free;
  end;
  Arrange(FX, FY, FWidth, FHeight, FLastStatus);
end;

end.
