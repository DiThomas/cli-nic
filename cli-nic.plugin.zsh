# cli-nic — show a temporary tooltip above your command line that explains
# the flags you are typing (docker, kubectl, mvn, ...).
#
# Works with plain zsh and oh-my-zsh. Nothing is executed or modified: the
# plugin only reads $BUFFER while you edit the command line.
#
# Configuration (set before the plugin is loaded, or change at any time):
#   NIC_ENABLED=1        1 = on, 0 = off  (see also: nic-toggle)
#   NIC_STYLE=above      above   = extra line above the prompt (default)
#                        message = zsh's message area below the command line
#   NIC_MODE=all         all     = explain every known flag on the line
#                        cursor  = explain only the last flag before the cursor
#   NIC_COLOR=179        256-colour code for the description text
#   NIC_FLAG_COLOR=81    256-colour code for the flag names
#   NIC_PREFIX='▸ '      text shown in front of the tooltip
#   NIC_EXTRA_DIR=~/.config/cli-nic   extra/override data files (*.nic)

typeset -g NIC_DIR="${0:A:h}"

: ${NIC_ENABLED:=1}
: ${NIC_STYLE:=above}
: ${NIC_MODE:=all}
: ${NIC_COLOR:=179}
: ${NIC_FLAG_COLOR:=81}
: ${NIC_PREFIX:='▸ '}
: ${NIC_EXTRA_DIR:=${XDG_CONFIG_HOME:-$HOME/.config}/cli-nic}

# --- state -------------------------------------------------------------------
typeset -gA _NIC_DESC _NIC_VAL _NIC_SUBCMD _NIC_NESTED _NIC_STOP _NIC_TOOLALIAS
typeset -ga _nic_entries _nic_scopes
typeset -g  _NIC_TIP="" _NIC_NL=$'\n' _nic_tool="" _nic_d="" _nic_busy=0
typeset -gi _nic_v=0 _nic_takes=0

# --- data loading ------------------------------------------------------------
# Line format:   scope[,scope...]|flag[=][,flag[=]...]|description
#   scope "*"    applies to every subcommand of the tool
#   trailing "=" marks a flag that takes a value (so the value is not mistaken
#                for a subcommand / positional argument)
#   a "flag" without a leading dash explains a positional word (e.g. mvn "clean")
# Directives:    @subcommands | @nested w1 w2 | @stop sub1 sub2 | @alias a1 a2
_nic_load_file() {
  emulate -L zsh
  local file=$1 tool=${1:t:r} line scope rest flags desc s f a val
  local -a dir scopes flaglist
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -z $line || $line == \#* ]] && continue
    if [[ $line == @* ]]; then
      dir=(${=line})
      case ${dir[1]} in
        @subcommands) _NIC_SUBCMD[$tool]=1 ;;
        @nested)      _NIC_NESTED[$tool]=" ${(j: :)dir[2,-1]} " ;;
        @stop)        _NIC_STOP[$tool]=" ${(j: :)dir[2,-1]} " ;;
        @alias)       for a in ${dir[2,-1]}; do _NIC_TOOLALIAS[$a]=$tool; done ;;
      esac
      continue
    fi
    scope=${line%%|*};  rest=${line#*|}
    flags=${rest%%|*};  desc=${rest#*|}
    scopes=(${(s:,:)scope})
    flaglist=(${(s:,:)flags})
    for s in $scopes; do
      for f in $flaglist; do
        val=0
        if [[ $f == *= ]]; then val=1; f=${f%=}; fi
        _NIC_DESC[${tool}:${s}:${f}]=$desc
        _NIC_VAL[${tool}:${s}:${f}]=$val
      done
    done
  done < "$file"
  _NIC_TOOLALIAS[$tool]=$tool
}

_nic_load_all() {
  emulate -L zsh
  setopt null_glob
  local f
  _NIC_DESC=() _NIC_VAL=() _NIC_SUBCMD=() _NIC_NESTED=() _NIC_STOP=() _NIC_TOOLALIAS=()
  for f in "$NIC_DIR"/data/*.nic "$NIC_EXTRA_DIR"/*.nic; do
    _nic_load_file "$f"
  done
}

# --- parsing -----------------------------------------------------------------
# Look up $2 in the current scopes of tool $1. Sets _nic_d / _nic_v.
_nic_find() {
  local s k
  for s in "${_nic_scopes[@]}"; do
    k="${1}:${s}:${2}"
    if (( ${+_NIC_DESC[$k]} )); then
      _nic_d=${_NIC_DESC[$k]}
      _nic_v=${_NIC_VAL[$k]}
      return 0
    fi
  done
  return 1
}

# Explain one "-x" / "--long" token. Appends "label<TAB>description" entries.
# Sets _nic_takes=1 when the *next* word is this flag's value.
_nic_flag() {
  local tok=$1 name=${1%%=*} ch i
  _nic_takes=0
  if _nic_find $_nic_tool $name; then
    _nic_entries+=("${name}"$'\t'"${_nic_d}")
    (( _nic_v )) && [[ $tok != *=* ]] && _nic_takes=1
    return 0
  fi
  [[ $name == --* ]] && return 1
  (( ${#name} > 2 )) || return 1
  # "-rm" is not a flag, but "--rm" is: probably a typo.
  if _nic_find $_nic_tool "--${name#-}"; then
    _nic_entries+=("${name}"$'\t'"not a flag – did you mean --${name#-}? (${_nic_d})")
    return 0
  fi
  # Bundled short flags: -it, -qB, or flag with attached value: -p8080:80, -Dkey=v
  for (( i = 2; i <= ${#name}; i++ )); do
    ch="-${name[i]}"
    _nic_find $_nic_tool $ch || break
    _nic_entries+=("${ch}"$'\t'"${_nic_d}")
    if (( _nic_v )); then
      (( i == ${#name} )) && [[ $tok != *=* ]] && _nic_takes=1
      break
    fi
  done
  return 0
}

# Analyse a command line. Fills _nic_entries. Returns 1 if not a known tool.
_nic_scan() {
  emulate -L zsh
  setopt extendedglob
  _nic_entries=()
  local -a w
  w=(${(z)1})
  (( ${#w} )) || return 1
  local cmd=${w[1]:t}
  local tool=${_NIC_TOOLALIAS[$cmd]}
  [[ -n $tool ]] || return 1
  _nic_tool=$tool
  _nic_scopes=('*')

  local n=${#w} i=2 tok sub= sub2=
  if (( ${+_NIC_SUBCMD[$tool]} )); then
    while (( i <= n )); do
      tok=${w[i]}
      [[ $tok == -- ]] && return 0
      if [[ $tok == -* ]]; then
        _nic_flag $tok
        (( i += 1 + _nic_takes ))
      else
        sub=$tok; (( i++ )); break
      fi
    done
    [[ -n $sub ]] || return 0
    _nic_scopes=($sub '*')
    if [[ ${_NIC_NESTED[$tool]} == *" $sub "* ]]; then
      while (( i <= n )); do
        tok=${w[i]}
        [[ $tok == -- ]] && return 0
        if [[ $tok == -* ]]; then
          _nic_flag $tok
          (( i += 1 + _nic_takes ))
        else
          sub2=$tok; (( i++ )); break
        fi
      done
      [[ -n $sub2 ]] && _nic_scopes=("$sub $sub2" $sub2 $sub '*')
    fi
  fi

  local stop=${_NIC_STOP[$tool]}
  while (( i <= n )); do
    tok=${w[i]}
    [[ $tok == -- ]] && break
    if [[ $tok == -* ]]; then
      _nic_flag $tok
      (( i += 1 + _nic_takes ))
    else
      # first positional of e.g. "docker run IMAGE": the rest is the container's command
      [[ -n $stop && $stop == *" ${sub2:-$sub} "* ]] && break
      _nic_find $tool $tok && _nic_entries+=("${tok}"$'\t'"${_nic_d}")
      (( i++ ))
    fi
  done
  return 0
}

# Build the tooltip text (prompt-escape format) for BUFFER $1 / LBUFFER $2 into REPLY.
_nic_build_tip() {
  emulate -L zsh
  REPLY=""
  local -a ents
  if [[ $NIC_MODE == cursor ]]; then
    _nic_scan "$2" || return 1
    (( ${#_nic_entries} )) && ents=("${_nic_entries[-1]}")
  else
    _nic_scan "$1" || return 1
    ents=("${_nic_entries[@]}")
  fi
  (( ${#ents} )) || return 0

  local cols=${COLUMNS:-80}
  (( cols >= 20 )) || cols=80
  local avail=$(( cols - ${#NIC_PREFIX} - 1 ))
  local out="%F{${NIC_COLOR}}${NIC_PREFIX//\%/%%}%f"
  local e label desc text sep room
  local -i used=0 seglen
  local -A seen
  for e in "${ents[@]}"; do
    label=${e%%$'\t'*}; desc=${e#*$'\t'}
    (( ${+seen[$label]} )) && continue
    seen[$label]=1
    text="${label}: ${desc}"
    sep=""; (( used )) && sep=" │ "
    seglen=$(( ${#sep} + ${#text} ))
    if (( used + seglen > avail )); then
      room=$(( avail - used - ${#sep} - 1 ))
      if (( room > 8 )); then
        text="${text[1,room]}…"
        out+="%F{240}${sep}%f%F{${NIC_COLOR}}${text//\%/%%}%f"
        used=1
      fi
      break
    fi
    out+="%F{240}${sep}%f%F{${NIC_FLAG_COLOR}}${label//\%/%%}%f%F{${NIC_COLOR}}: ${desc//\%/%%}%f"
    (( used += seglen ))
  done
  (( used )) && REPLY=$out
}

# --- ZLE integration ---------------------------------------------------------
_nic_w_update() {
  (( _nic_busy )) && return 0
  local tip="" first=${${BUFFER%%[[:space:]]*}:t}
  if [[ $NIC_ENABLED == 1 && -n ${_NIC_TOOLALIAS[$first]} ]]; then
    _nic_build_tip "$BUFFER" "$LBUFFER"
    tip=$REPLY
  fi
  if [[ $NIC_STYLE == message ]]; then
    _NIC_TIP=$tip
    zle -M "${(%)tip}"
    return 0
  fi
  if [[ $tip != $_NIC_TIP ]]; then
    _NIC_TIP=$tip
    _nic_busy=1
    zle reset-prompt
    _nic_busy=0
  fi
  return 0
}

# Runs at the start of every prompt (after theme/precmd code): make sure the
# tooltip line is part of PROMPT.
_nic_w_init() {
  if [[ $NIC_STYLE == above && $PROMPT != *'${_NIC_TIP'* ]]; then
    setopt prompt_subst
    PROMPT='${_NIC_TIP:+${_NIC_TIP}${_NIC_NL}}'$PROMPT
  fi
  _NIC_TIP=""
  return 0
}

# The command was accepted: drop the tooltip so it does not stay in scrollback.
_nic_w_finish() {
  if [[ -n $_NIC_TIP ]]; then
    _NIC_TIP=""
    [[ $NIC_STYLE == above ]] && zle reset-prompt
  fi
  return 0
}

# --- user commands -----------------------------------------------------------
# nic-explain docker run --rm -p 8080:8080 my-image:dev
nic-explain() {
  emulate -L zsh
  (( $# )) || { print -u2 "usage: nic-explain <command line...>"; return 2 }
  _nic_scan "${(j: :)${(q)@}}" || { print -u2 "nic: no data for '${1:t}'"; return 1 }
  (( ${#_nic_entries} )) || { print "nic: nothing to explain"; return 0 }
  local e
  for e in "${_nic_entries[@]}"; do
    printf '%-26s %s\n' "${e%%$'\t'*}" "${e#*$'\t'}"
  done
}

nic-toggle() {
  if [[ $NIC_ENABLED == 1 ]]; then NIC_ENABLED=0; print "cli-nic: off"
  else NIC_ENABLED=1; print "cli-nic: on"; fi
}

nic-reload() { _nic_load_all && print "cli-nic: reloaded ${#_NIC_DESC} entries"; }

# --- init --------------------------------------------------------------------
_nic_load_all

if [[ -o interactive ]]; then
  autoload -Uz add-zle-hook-widget
  zle -N _nic_w_update
  zle -N _nic_w_init
  zle -N _nic_w_finish
  add-zle-hook-widget line-pre-redraw _nic_w_update
  add-zle-hook-widget line-init       _nic_w_init
  add-zle-hook-widget line-finish     _nic_w_finish
fi
