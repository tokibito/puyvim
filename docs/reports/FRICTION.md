# FRICTION

Puy 0.4.0で `puyvim` を書いていて見つけた不具合、不足しているAPI、書きにくい点。

- 番号: `F-nn`。見出しは「F-01 種類・影響: 内容」とする
- 種類: **不足** / **不具合** / **書きにくさ**
- 影響: 高(外部コマンドや大きな迂回が必要) / 中(迂回できるが手間か損失がある) / 低
- それぞれに、再現コードと迂回の方法を書く

再現コードは `puy run ファイル` でそのまま試せる。コンパイルエラーになるものは、その番号を書いた。

## F-01 不足・中: CP932とEUC-JPの文字コードがない

`TEncoding` にも標準ライブラリのほかの場所にもない。Windowsの古いファイルや、`cmd` のコマンドの出力を読むのに要る。

```pascal
program F01;
uses System.SysUtils;
begin
  var Bytes: TBytes := [$93, $FA];
  WriteLn(TEncoding.GetEncoding(932).GetString(Bytes)); // 「日」にならず、エラーになる
end.
```

迂回: 変換の表を自分で作り、リソースにした(DECISIONS D-10)。

## F-02 書きにくさ・中: 行末のない出力が、端末に出てこない

`TConsole.Output` に書いたバイト列は、改行が来るまでたまる。画面を描く出力には改行がない。
端末で動かすと、次の例の文字は1.5秒後に出る。

```pascal
program F02;
uses Puy.Console, Puy.Tasks, System.SysUtils;
begin
  var Bytes := TEncoding.UTF8.GetBytes('no line end');
  TConsole.Output.WriteBuffer(Bytes, Length(Bytes));
  TTask.Select([TTask.After(1500)]);
end.
```

迂回: 書くたびに、組み込みの `Flush(Output)` を呼ぶ。`TStream` のほうに `Flush` があると分かりやすい。

## F-03 書きにくさ・中: rawモードが、手続きを呼んでいる間しか続かない

`TConsole.WithRawMode(手続き)` しかなく、途中で一度抜けて戻ることができない。エディタは `:!` とCtrl-Zのたびに抜ける。
編集の処理の奥から抜けたいので、処理全体を別のタスクで動かし、メインのタスクが `WithRawMode` を何度も呼ぶ形になった(D-05)。
`TConsole.EnterRawMode` と `LeaveRawMode` か、`WithRawMode` の中で使える `WithCookedMode` がほしい。

## F-04 不足・中: 動いているプログラムの標準入力を替えられない

`git log | puyvim -` では、標準入力から本文を、端末からキーを読む。`TConsole.Input` は標準入力に決まっていて、
`WithRawMode` も同じものを使う。`/dev/tty` を開いても、rawモードにする方法がない。

```pascal
program F04;
uses Puy.Console;
begin
  TConsole.SetInput('/dev/tty'); // E0700: `TConsole` has no member `SetInput`
end.
```

迂回: 本文を一時ファイルに置き、標準入力を端末につないで、自分を起動し直す(D-05)。

Windowsでは、これもそのままではできない。`TStdio.FromFile('CONIN$')` は読み取り専用で開くので、子の `WithRawMode` が
`EInOutError`(Access is denied)になる。コンソールのモードを変えるには、書き込みもできる形で開く必要がある。
PowerShellからWindowsの関数を呼んで開き直し、そこから自分を起動している。起動が1秒ほど遅くなる。

## F-05 不足・低: TOMLの値から、行番号が分からない

書式の誤りには行番号が付くが、読めた値にはない。「この項目の値がおかしい」と行番号付きで知らせられない。
puybox F-12(YAML)と同じ。

```pascal
program F05;
uses Puy.Toml;
begin
  var Root := TToml.Parse('a = 1'#10'b = 2');
  WriteLn(Root['b'].Line); // E0700: `TTomlValue` has no member `Line`
end.
```

迂回: 設定ファイルの行を自分で見て、節と項目の名前から行を探す。

## F-06 書きにくさ・中: ファイルの失敗の例外が2系統ある

「見つからない」は `EInOutError` の仲間、「権限がない」「ディレクトリだった」は `EStreamError` の仲間の `EFOpenError` や
`EFCreateError` になる。共通の親は `Exception` しかない。同じ `TFile` の中でも、`Delete` の「権限がない」は `EInOutError`。
`EInOutError` だけを捕まえるプログラムは、rootで試すと動き、利用者のところで落ちる。実際にそうなり、CIで見つかった。

```pascal
program F06;
uses System.IOUtils, System.SysUtils;
begin
  try
    TFile.ReadAllBytes('/');
  except
    on E: EInOutError do
      WriteLn('ここには来ない');
    on E: Exception do
      WriteLn(E.ClassName); // EFOpenError
  end;
end.
```

迂回: ファイルを扱うところでは、`EInOutError` と `EStreamError` の両方を捕まえる。

## F-07 書きにくさ・低: `out` の引数に渡すだけの変数に、警告が出る

値が要らないことはよくある。`_` のような書き方もない。

```pascal
program F07;
procedure Get(out X: Integer);
begin
  X := 1;
end;
begin
  var Unused: Integer;
  Get(Unused); // W0001: unused variable `Unused`
end.
```

迂回: `{$WARN unused-variable OFF}` で囲む。

## F-08 書きにくさ・低: 待ち時間0の `TTask.After` では、ほかのタスクが進まない

`TTask.Select([読み取り, TTask.After(0)])` で「届いているかだけを見る」つもりが、何度呼んでも読み取りが終わらない。
次の例を `echo x | ./f08` のように動かすと、20万回呼んでも届かず、`After(1)` に変えると1回目で届く。

```pascal
program F08;
uses Puy.Console, Puy.Tasks, System.SysUtils;
begin
  var Reading := TTask.Detached<Integer>(
    function: Integer
    begin
      var Bytes: TBytes := nil;
      SetLength(Bytes, 10);
      Result := TConsole.Input.Read(Bytes, 10);
    end
  );
  var Tries := 0;
  while (Tries < 200000) and (TTask.Select([Reading, TTask.After(0)]) = 1) do
    Inc(Tries);
  WriteLn(Tries); // 200000
end.
```

迂回: 1ミリ秒待つ。長い処理の中では、50ミリ秒に1回だけにする。

## F-09 不足・低: `sigCont` を見張れない

`TSignals.Watch([TSignal.sigCont])` は `EArgumentException`(sigCont cannot be watched)になる。外から止められたプログラムが
`fg` で戻ったとき、画面とrawモードを戻すきっかけがない。

迂回: 時計を見て、1秒以上飛んでいたら、止まっていたとみなす。

## F-10 不足・低: 列挙型の定数の配列が書けない

puybox F-13と同じ。

```pascal
program F10;
type
  TColor = (Red, Green);
const
  Both: array[0..1] of TColor = (TColor.Red, TColor.Green); // E0702
begin
  WriteLn(Ord(Both[1]));
end.
```

迂回: 文字列の定数から実行時に作るか、`case` で書く。

## F-11 書きにくさ・低: ワークスペースの根から、1つのパッケージのテストだけを動かせないことがある

`puy test` は全部のパッケージを正しく動かすが、`puy test packages/core` では、`tests/` にある共通のユニット
(`Puyvim.Core.Support`)が見つからず、E0700になる。

迂回: パッケージのフォルダに移ってから `puy test` を動かす。

## F-12 不足・中: 書記素クラスタの区切りと、端末での表示幅を求める機能がない

正規表現の `\X` も使えない。Puyでは `Puy.Text`(`NextGrapheme`、`PreviousGrapheme`、`TextWidth` など)の仕様が決まっていて、実装待ち。

```pascal
program F12;
uses System.RegularExpressions;
begin
  WriteLn(TRegEx.Matches('👍🏽🇯🇵', '\X').Count); // ERegularExpressionError
end.
```

迂回: Unicodeのデータから作った表で、自分で区切り、幅を数える(DECISIONS D-16、D-17)。正規表現の `\p{gcb=…}` を組み合わせて区切ることもできる。

## F-13 不足・中: ブラウザーで動くプログラムに、端末がない

`puy build --target web` のプログラムでは、`TConsole.IsTerminal` がいつもFalseで、`Size` と `WithRawMode` は例外になる。標準入力のパイプ
(`stdin: { pipe: true }`)と `onStdout` はあるので、xterm.jsとは文字をやり取りできる。足りないのは、端末であることと大きさを伝える方法。

```pascal
program F13; // puy build --target web f13.pas
uses Puy.Console, System.SysUtils;
begin
  WriteLn(TConsole.IsTerminal(TStandardStream.Input)); // FALSE
  try
    WriteLn(TConsole.Size.Columns);
  except
    on E: Exception do
      WriteLn(E.Message); // none of the standard streams is a terminal with a size
  end;
  try
    TConsole.WithRawMode(procedure begin end);
  except
    on E: Exception do
      WriteLn(E.Message); // standard input is not a terminal
  end;
end.
```

迂回: 大きさは `TBrowser.Expose` の関数でページから受け取り、rawモードは使わない(DECISIONS D-18)。
`start({ terminal: { columns, rows } })` と `run.terminal.resize(columns, rows)` があれば、端末のプログラムの多くがそのままブラウザーで動く。

## F-14 不具合・低: `TFileSystem.Install` のあとも、作業フォルダが元のまま

`TMemoryFileSystem.Create('/demo')` を使うと、相対パスのファイルは `/demo` にできるのに、`GetCurrentDir` と `TPath.GetFullPath` は元の
ファイルシステムの作業フォルダを返す。相対パスを絶対パスに直してから開くと、別の場所を見てしまう。

```pascal
program F14;
uses Puy.Testing, System.IOUtils, System.SysUtils;
begin
  TFileSystem.Install(TMemoryFileSystem.Create('/demo'));
  TFile.WriteAllText('a.txt', 'x');
  WriteLn(TFile.Exists('/demo/a.txt')); // TRUE
  WriteLn(GetCurrentDir);               // 起動したフォルダ。/demoではない
  WriteLn(TPath.GetFullPath('a.txt'));  // 起動したフォルダの下
end.
```

迂回: `core` の `TMemoryHost` を使う。
