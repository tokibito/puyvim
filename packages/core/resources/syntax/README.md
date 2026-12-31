# Language definitions

`languages.toml` says how to find the language of a file, and `NAME.toml` has its colors. Definitions of your own go to the folder
`syntax` next to `config.toml`; there, one file has both, with `name`, `extensions`, `file_names`, `first_line` and `options` at its
top.

```toml
name = "ini"
extensions = ["ini", "cfg"]
ignore_case = true          # for the words and the patterns
word_characters = "-"       # belong to words, besides letters, digits and `_`

[words]                     # role = the words that have it
constant = "yes no on off"

[[rule]]                    # the first rule that matches wins; words come before the rules
match = '^\s*\[[^]]*\]'
role = "title"

[[rule]]                    # a region, which can go over several lines
start = '"'
end = '"'
skip = '\\.'                # has no meaning inside
role = "string"
one_line = true             # ends with its line
```

- Patterns are those of Vim with `\v` before them. They see one line at a time.
- Roles: `comment`, `keyword`, `string`, `number`, `type`, `function`, `constant`, `operator`, `preprocessor`, `tag`, `title`,
  `emphasis`, `added`, `removed`, `changed`, `error`, `todo`.
- More for regions: `end_role` for the text of both ends, `nested = true`, `name`, and `contains` with the names of the contexts whose
  rules hold inside. `in` lists where a rule holds; without it that is `main`, the text outside of regions.
- `[dialects.NAME]` has words like `[words]` that only count with `dialect = "NAME"` in the settings for the language.
- Rules with the role `operator` only count with `highlight_operators = true` in the settings for the language.
