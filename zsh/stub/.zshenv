# Machine-local stub, copied once by zsh/setup.sh. Scripts and agent shells: pass a glob that matches
# nothing through as written, as bash does, instead of dropping the whole command. Prompts keep zsh's.
[[ -o interactive ]] || setopt no_nomatch
