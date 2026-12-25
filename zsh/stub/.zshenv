# A shell that inherits ZDOTDIR reads this instead of ~/.zshenv; load the same file.
source "${DOTCONFIG:-$HOME/dotconfig}/zsh/.zshenv"
