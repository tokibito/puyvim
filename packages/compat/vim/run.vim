" Runs the cases of a JSON file in the real Vim and writes what comes out as JSON, one line for each case.
"   vim -u DEFAULTS -N -i NONE -n --not-a-term -T dumb --cmd 'let g:cases="IN" | let g:results="OUT"' -S run.vim
set encoding=utf-8
let s:has_setup = 0

function s:Prepare()
  set nomore noswapfile hidden viminfo=
  set lines=24 columns=80
  filetype plugin indent off
endfunction
call s:Prepare()

" The line and the character, counted in UTF-16, of a position
function s:Pos(mark)
  let p = getpos(a:mark)
  if p[1] == 0
    return [0, 0]
  endif
  let line = getline(p[1])
  let index = p[2] - 1 >= strlen(line) ? strchars(line, 1) : charidx(line, p[2] - 1)
  return [p[1], strutf16len(strcharpart(line, 0, index, 1))]
endfunction

function s:Run(case)
  if s:has_setup
    set all&
    source $VIMRUNTIME/defaults.vim
    call s:Prepare()
  endif
  let s:has_setup = !empty(a:case.setup)
  enew!
  setlocal undolevels=-1
  call setline(1, a:case.text)
  setlocal undolevels=1000
  for name in split('abcdefghijklmnopqrstuvwxyz0123456789-', '\zs')
    call setreg(name, [])
  endfor
  let @/ = ''
  delmarks!
  clearjumps
  setlocal scroll=0
  call setcharsearch({'char': ''})
  for command in a:case.setup
    execute command
  endfor
  call cursor(a:case.line, byteidx(getline(a:case.line), 0) + 1)
  execute 'normal! ' . a:case.line . 'G0'
  if a:case.col > 0
    execute 'normal! ' . a:case.col . 'l'
  endif
  redraw
  let v:errmsg = ''
  let keys = eval('"' . substitute(escape(a:case.keys, '\"'), '<', '\\<', 'g') . '"')
  try
    call feedkeys(keys, 'tx')
  catch
  endtry
  let result = {'mode': mode(), 'cursor': s:Pos('.')}
  if mode() ==# 'n'
    redraw
  endif
  let result.top = line('w0')
  if mode() !=# 'n'
    call feedkeys("\<Esc>", 'tx')
  endif
  let result.lines = getline(1, '$')
  let result.registers = {}
  for name in split('"abcdefghijklmnopqrstuvwxyz0123456789-', '\zs')
    let text = getreg(name, 1, 1)
    if !empty(text)
      let result.registers[name] = [getregtype(name)[0] ==# "\<C-v>" ? 'b' : getregtype(name), text]
    endif
  endfor
  let result.search = @/
  let result.marks = {}
  for name in split('[]<>.^abc', '\zs')
    let pos = s:Pos("'" . name)
    if pos[0] > 0
      let result.marks[name] = pos
    endif
  endfor
  if has_key(result.marks, '>') && visualmode() ==# 'V'
    let result.marks['>'][1] = 0
    let result.marks['<'][1] = 0
  endif
  let number = bufnr('%')
  enew!
  execute 'bwipeout! ' . number
  return result
endfunction

for s:case in json_decode(join(readfile(g:cases), "\n"))
  call writefile([json_encode(s:Run(s:case))], g:results, 'a')
endfor
qall!
